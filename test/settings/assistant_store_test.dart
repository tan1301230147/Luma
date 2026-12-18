import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/assistants/assistant_store.dart';

class _ProfilesVault extends Vault {
  Json? profiles;
  bool fail = false;
  @override
  Future<List> loadRows() async => [];
  @override
  Future<dynamic> read(String name) async => profiles;
  @override
  Future<void> save(String name, Object data) async {
    expect(name, 'assistants');
    if (fail) throw StateError('write failed');
    profiles = jsonDecode(jsonEncode(data));
  }
}

void main() {
  const editor = AssistantProfile(
    id: 'editor',
    name: '编辑',
    language: '中文',
    style: '简洁',
    prompt: '校对文字',
    toolOverrides: {
      'local': false,
      'web_search': false,
      'code_interpreter': true,
      'web_fetch': true,
    },
    skillIds: ['proofread'],
    mcpServerIds: ['one'],
    mcpToolIds: ['one:read'],
  );

  test(
    'Request overrides never change the provider or grant unsupported tools',
    () {
      const original = Gateway(prompt: '原始提示词', key: 'sample-key');
      final request = editor.apply(original);
      expect(request.instructions, contains('校对文字'));
      expect(request.instructions, contains('简洁'));
      expect(request.instructions, contains('中文'));
      expect(request.key, 'sample-key');
      expect(request.localTools, isFalse);
      expect(request.enabledTools, ['code_interpreter']);
      expect(original.enabledTools, ['web_search']);
      expect(original.instructions, '原始提示词');
      expect(original.tools, isTrue);
    },
  );

  test(
    'Switching assistant defaults leaves provider settings intact and handles removed models',
    () {
      final book = Book([
        const Gateway(id: 'one'),
        const Gateway(id: 'two', label: '第二个'),
      ]);
      const profile = AssistantProfile(
        providerId: 'two',
        model: 'gpt-6.2-sol',
        effort: 'high',
      );
      final selected = profile.defaults(book);
      expect(selected.index, 1);
      expect(selected.active.model, 'gpt-6.2-sol');
      expect(selected.active.effort, 'high');
      expect(book.active.id, 'one');
      expect(book.items.last.reasoning, isEmpty);
      final changed = Book([
        book.active,
        const Gateway(id: 'two', models: [defaultModel]),
      ]);
      expect(profile.defaults(changed), same(changed));
      final removed = book.remove(1);
      expect(profile.defaults(removed), same(removed));
    },
  );

  test(
    'Persisted selections keep permissions separate, with failed writes and stale IDs',
    () async {
      final vault = _ProfilesVault();
      final store = AssistantStore(vault);
      await store.load();
      await store.save(editor);
      await store.select('editor');
      final reloaded = AssistantStore(vault);
      await reloaded.load();
      expect(reloaded.active.name, '编辑');
      expect(reloaded.active.skillIds, ['proofread']);
      expect(reloaded.active.mcpToolIds, ['one:read']);
      expect(reloaded.active.mcpServerIds, ['one']);
      expect(reloaded.byId('deleted').skillIds, isEmpty);
      expect(reloaded.byId('deleted').mcpServerIds, isEmpty);
      vault.fail = true;
      await expectLater(reloaded.remove('editor'), throwsStateError);
      expect(reloaded.active.id, 'editor');
      vault.fail = false;
      await reloaded.remove('editor');
      expect(reloaded.active.name, 'Luma');
      expect(reloaded.active.mcpToolIds, isEmpty);
    },
  );
}
