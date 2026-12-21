import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/services/skills/skill_store.dart';

LumaSkill example([String body = '提炼会议结论']) => LumaSkill(
  name: 'minutes',
  description: '整理会议纪要和待办事项',
  source: '示例.zip',
  body: body,
  references: const {
    'references/template.md': '示例模板',
    'references/private.md': '其他资料',
  },
);

void main() {
  late SkillStore store;
  late FileVault vault;
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('luma-skill-test-');
    addTearDown(() => dir.delete(recursive: true));
    vault = FileVault(dir);
    store = SkillStore(vault);
    await store.load();
    await store.install(example());
  });

  test(
    'Skill reload preserves approved paths without adding code to model prompts',
    () async {
      final item = store.items.single;
      final data = {
        ...item.toJson(),
        'scripts': {'scripts/main.py': 'print("PRIVATE_SOURCE")'},
      };
      await store.install(
        LumaSkill.fromJson(data),
        replace: item.id,
        enabled: true,
      );
      final loaded = SkillStore(vault);
      await loaded.load();
      expect(loaded.items.single.toJson()['scripts'], data['scripts']);
      expect(loaded.promptFor('@minutes'), isNot(contains('PRIVATE_SOURCE')));
      expect(loaded.promptFor('@minutes'), isNot(contains('skill_python')));
      final instructions = skillInstructions(
        loaded.match('@minutes'),
        '@minutes',
        python: true,
      );
      expect(instructions, contains('skill_python'));
      expect(instructions, contains('流程与输出规范'));
      expect(instructions, isNot(contains('PRIVATE_SOURCE')));
      expect(
        () => LumaSkill.fromJson({
          ...data,
          'scripts': {'scripts/../outside.py': 'bad'},
        }),
        throwsFormatException,
      );
    },
  );

  test('disabled, unassigned and near matches never enter a prompt', () async {
    expect(store.promptFor('@minutes'), isEmpty);
    final id = store.items.single.id;
    await store.configure(id, enabled: true, automatic: false);
    expect(store.promptFor('@minutes', skillIds: const []), isEmpty);
    expect(store.promptFor('请生成会议纪要'), isEmpty);
    expect(store.promptFor('@minutes', skillIds: [id]), contains('提炼会议结论'));
    expect(store.promptFor('@minutes-later'), isEmpty);
    expect(store.promptFor('one@minutes.example'), isEmpty);
  });

  test(
    'match on description, include only explicitly requested references',
    () async {
      await store.configure(store.items.single.id, enabled: true);
      expect(store.promptFor('请生成会议纪要'), contains('提炼会议结论'));
      expect(store.promptFor('请生成会议纪要'), contains('相关的部分'));
      expect(store.promptFor('测试无关话题'), isEmpty);
      expect(store.promptFor('@minutes'), isNot(contains('示例模板')));
      final selected = store.promptFor('@minutes 使用 references/template.md');
      expect(selected, contains('示例模板'));
      expect(selected, isNot(contains('其他资料')));
      expect(
        store.promptFor('@minutes references/template.md.bak'),
        isNot(contains('示例模板')),
      );
    },
  );

  test(
    'failed update preserves original, successful update keeps binding until deletion',
    () async {
      final id = store.items.single.id;
      final blocked = Directory('${vault.file("skills").path}.$pid.tmp');
      await blocked.create();
      await expectLater(
        store.install(example('新版'), replace: id),
        throwsA(isA<FileSystemException>()),
      );
      expect(store.items.single.body, '提炼会议结论');
      await blocked.delete();
      await store.install(example('新版'), replace: id, enabled: true);
      final next = SkillStore(vault);
      await next.load();
      expect(next.promptFor('@minutes', skillIds: [id]), contains('新版'));
      await next.remove(id);
      await next.install(example(), enabled: true);
      expect(next.promptFor('@minutes', skillIds: [id]), isEmpty);
    },
  );

  test(
    'Explicit skills share limits and auto matching selects just one',
    () async {
      for (var i = 1; i <= 4; i++) {
        await store.install(
          LumaSkill(
            name: 'role$i',
            description: '共同任务',
            body: '甲' * 6000,
            source: 'local',
            references: {
              'references/one.md': '乙' * 3000,
              'references/two.md': '乙' * 3000,
              'references/other.md': '未指定',
            },
          ),
          enabled: true,
        );
      }
      final text = store.promptFor(
        '@role1 @role2 @role3 @role4 references/one.md references/two.md',
      );
      expect('【技能 '.allMatches(text), hasLength(3));
      expect('甲'.allMatches(text), hasLength(12000));
      expect('乙'.allMatches(text), hasLength(6000));
      expect(text, isNot(contains('未指定')));
      expect(store.match('共同任务'), hasLength(1));
    },
  );
}
