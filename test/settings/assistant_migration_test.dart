import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/assistants/assistant_store.dart';
import 'package:luma_agent/features/chat/chat_controller.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/infrastructure/storage/conversation_store.dart';
import 'package:luma_agent/services/attachments/store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FileVault vault;
  setUp(() async {
    final root = await Directory.systemTemp.createTemp('luma-profile-');
    addTearDown(() => root.delete(recursive: true));
    vault = FileVault(root);
    await vault.save('gateway', {
      'items': [
        for (final id in ['one', 'two'])
          {
            'id': id,
            'label': id,
            'url': 'https://$id.example.invalid/v1',
            'key': 'synthetic',
            'model': defaultModel,
            'responses': true,
            'prompt': '原文 $id',
            'tools': true,
            'apiTools': ['web_search'],
          },
      ],
    });
    await vault.save('assistants', {
      'selected': 'editor',
      'profiles': [
        {
          'id': 'default',
          'name': 'Luma',
          'prompt': '自定义',
          'effort': 'high',
          'toolOverrides': {'web_search': true},
        },
        {
          'id': 'editor',
          'name': '编辑',
          'providerId': 'two',
          'model': defaultModel,
          'toolOverrides': {'web_search': false, 'local': false},
          'skillIds': ['check'],
        },
      ],
    });
  });

  test(
    'Retain inherited role and merge conflicting old grants only once',
    () async {
      final store = AssistantStore(vault);
      await store.load();
      expect(store.warnings.join(), contains('2 个模型'));
      expect(store.migrationChanges.join(), contains('联网搜索'));
      expect(store.migrationChanges.join(), contains('two'));
      expect(store.migrationChanges.join(), isNot(contains('synthetic')));
      expect(store.active.prompt, '原文 two');
      expect(store.byId('default').prompt, '自定义');
      expect(store.active.skillIds, ['check']);
      final persisted = jsonEncode(await vault.read('assistants'));
      for (final key in ['toolOverrides', 'effort', 'synthetic']) {
        expect(persisted, isNot(contains(key)));
      }
      final book = Book.read(await vault.read('gateway'));
      expect(book.items.every((g) => g.prompt.isEmpty), isTrue);
      expect(book.items.first.uses('web_search'), isFalse);
      expect(book.items.last.uses('web_search'), isFalse);
      expect(book.items.last.localTools, isFalse);
      await vault.save(
        'gateway',
        book.put(1, book.items.last.withTools(['web_search'])).toJson(),
      );
      final again = AssistantStore(vault);
      await again.load();
      final reopened = Book.read(await vault.read('gateway'));
      expect(again.active.apply(reopened.active).uses('web_search'), isTrue);
      expect(again.warnings, isEmpty);
    },
  );

  test(
    'A failed migration leaves both inputs intact and retries the pair',
    () async {
      final config = vault.file('gateway');
      final roles = vault.file('assistants');
      final original = await config.readAsString();
      final originalRoles = await roles.readAsString();
      final blocker = Directory('${roles.path}.$pid.tmp');
      await blocker.create();
      final store = AssistantStore(vault);
      final safe = await store.loadWithBook(
        Book.read(await vault.read('gateway')),
      );
      expect(store.migrationPending, isTrue);
      expect(safe.items.last.enabledTools, isEmpty);
      expect(store.active.prompt, '原文 two');
      expect(await config.readAsString(), original);
      expect(await roles.readAsString(), originalRoles);
      await expectLater(store.select('default'), throwsStateError);
      await blocker.delete();
      // A desktop user may repair either file before pressing Retry.
      final corrected = jsonDecode(original);
      corrected['items'].first['label'] = '更正后的备注';
      await vault.save('gateway', corrected);
      await store.load();
      expect(store.migrationPending, isFalse);
      expect(await roles.readAsString(), isNot(contains('toolOverrides')));
      expect(await config.readAsString(), isNot(contains('apiTools')));
      final restored = AssistantStore(vault);
      final next = await restored.loadWithBook(
        Book.read(await vault.read('gateway')),
      );
      expect(next.items.last.enabledTools, isEmpty);
      expect(next.items.first.label, '更正后的备注');
      expect(restored.active.prompt, '原文 two');
      expect(restored.warnings, isEmpty);
    },
  );

  test(
    'Retrying assistant migration keeps the live conversation and unsaved attachment writable',
    () async {
      final saved = Thread('https://two.example.invalid/v1')
        ..assistantId = 'editor'
        ..turns.add(Turn('原问题', defaultModel)..answer = '原回答');
      await ConversationStore(vault).save([saved]);
      final blocker = Directory('${vault.file("assistants").path}.$pid.tmp');
      await blocker.create();
      final scope = ProviderContainer(
        overrides: [vaultProvider.overrideWithValue(vault)],
      );
      addTearDown(scope.dispose);
      final loaded = Completer<ChatPhase>();
      scope.listen(chatProvider, (_, state) {
        if (state.phase != ChatPhase.loading && !loaded.isCompleted) {
          loaded.complete(state.phase);
        }
      }, fireImmediately: true);
      expect(
        await loaded.future.timeout(const Duration(seconds: 5)),
        ChatPhase.ready,
      );
      final controller = scope.read(chatProvider.notifier);
      expect(controller.assistants.migrationPending, isTrue);
      final current = controller.all.single;
      controller.open(current);
      final files = AttachmentStore(vault.root);
      final bytes = utf8.encode('未保存的附件');
      final imported = await files.importFiles([
        (
          name: '草稿.txt',
          length: () async => bytes.length,
          open: () => Stream.value(bytes),
        ),
      ]);
      current.draftAttachments = imported;
      controller.updateDraft('未落盘草稿');
      final anchor = ReadingAnchor(turnId: current.turns.single.id, offset: 32);
      controller.rememberPosition(current, anchor);
      await blocker.delete();
      final repaired = jsonDecode(await vault.file('gateway').readAsString());
      repaired['items'].last['prompt'] = '修复后的角色';
      await vault.save('gateway', repaired);
      await controller.assistants.reload!();
      expect(controller.assistants.migrationPending, isFalse);
      expect(controller.gateway.id, 'two');
      expect(controller.gateway.enabledTools, isEmpty);
      expect(controller.gateway.instructions, startsWith('修复后的角色'));
      expect(controller.current, same(current));
      expect(current.draft, '未落盘草稿');
      expect(current.anchor, same(anchor));
      controller.updateDraft('重试后继续编辑');
      expect(await controller.save(current), isTrue);
      expect(controller.all.single, same(current));
      expect(await files.read(imported.single), bytes);
      final restored = (await ConversationStore(vault).load()).single;
      expect(restored.id, saved.id);
      expect(restored.draft, '重试后继续编辑');
      expect(restored.anchor?.offset, 32);
      expect(restored.draftAttachments, imported);
      expect(restored.turns.single.answer, '原回答');
    },
  );

  test(
    'Invalid final profile rejects both documents before migration',
    () async {
      final data = await vault.read('assistants') as Json;
      data['profiles'].last['id'] = 'default';
      await vault.save('assistants', data);
      final config = await vault.file('gateway').readAsString();
      final store = AssistantStore(vault);
      await expectLater(store.load(), throwsFormatException);
      expect(store.loaded, isFalse);
      expect(await vault.file('gateway').readAsString(), config);
      expect(await vault.read('assistants'), data);
    },
  );

  test(
    'The original provider prompt survives when the built-in role has no file',
    () async {
      await vault.file('assistants').delete();
      final store = AssistantStore(vault);
      await store.load();
      expect(store.active.prompt, '原文 one');
      expect(store.active.skillIds, isEmpty);
      expect(store.active.mcpToolIds, isEmpty);
      expect(store.active.mcpServerIds, isEmpty);
      expect(store.active.providerId, isEmpty);
      final data = await vault.read('assistants') as Json;
      expect(data['version'], 2);
      expect(data['profiles'], hasLength(1));
      final book = Book.read(await vault.read('gateway'));
      expect(book.items.last.prompt, isEmpty);
      expect(
        store.active.apply(book.items.last).instructions,
        startsWith('原文 one'),
      );
    },
  );

  test(
    'Legacy documents retain URL normalization and trim matching model references',
    () async {
      final config = jsonDecode(await vault.file('gateway').readAsString());
      config['items'].last['url'] = 'https://two.example.invalid/v1/responses/';
      config['items'].last['model'] = '  $defaultModel ';
      await vault.save('gateway', config);
      final data = await vault.read('assistants') as Json;
      data['profiles'].last['model'] = '  $defaultModel ';
      await vault.save('assistants', data);
      final store = AssistantStore(vault);
      final next = await store.loadWithBook(
        Book.read(await vault.read('gateway')),
      );
      expect(next.items.last.url, 'https://two.example.invalid/v1');
      expect(store.active.model, defaultModel);
      expect(store.active.unavailable(next), isFalse);
    },
  );

  test(
    'A provider-only binding freezes its own default and never gains disabled local tools',
    () async {
      final config = jsonDecode(await vault.file('gateway').readAsString());
      final source = config['items'].last;
      source['tools'] = false;
      source['preferred'] = 'gpt-6.2-sol';
      source['models'] = [defaultModel, 'gpt-6.2-sol'];
      await vault.save('gateway', config);
      final data = await vault.read('assistants') as Json;
      final editor = data['profiles'].last;
      editor['model'] = '';
      editor['toolOverrides'] = {'local': true, 'code_interpreter': true};
      await vault.save('assistants', data);
      final store = AssistantStore(vault);
      await store.load();
      expect(store.active.model, 'gpt-6.2-sol');
      expect(store.active.providerId, 'two');
      final book = Book.read(await vault.read('gateway'));
      final selected = store.active.defaults(book);
      expect(selected.active.model, 'gpt-6.2-sol');
      expect(selected.active.localTools, isFalse);
      expect(selected.active.enabledTools, ['web_search']);
      expect(store.active.unavailable(book.remove(1)), isTrue);
    },
  );
}
