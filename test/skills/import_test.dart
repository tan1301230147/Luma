import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/services/skills/skill_package.dart';
import 'package:luma_agent/services/skills/skill_source.dart';
import 'package:luma_agent/services/skills/skill_store.dart';

const md = '---\nname: agenda\ndescription: >\n  编写会议议程\n---\n核实时间。';
Uint8List zip(Map<String, String> entries) {
  final archive = Archive();
  entries.forEach(
    (name, body) => archive.add(ArchiveFile.bytes(name, utf8.encode(body))),
  );
  return ZipEncoder().encodeBytes(archive);
}

void main() {
  test(
    'public DNS pinning, redirect allowlist and streamed size cap',
    () async {
      for (final ip in [
        '127.0.0.1',
        '10.0.0.1',
        '169.254.169.254',
        '172.18.0.1',
        '192.168.0.1',
        '::1',
        'fd00::a',
        '::ffff:10.0.0.1',
      ]) {
        expect(isPublicSkillAddress(InternetAddress(ip)), isFalse, reason: ip);
      }
      expect(isPublicSkillAddress(InternetAddress('8.8.8.8')), isTrue);
      final repo = Uri.https('github.com', '/org/repo');
      expect(
        skillRedirect(repo, 'https://codeload.github.com/example').host,
        'codeload.github.com',
      );
      expect(skillRedirect(repo, '/org/tools').path, '/org/tools');
      for (final location in [
        'https://other.example/path',
        'http://github.com/unsafe',
        'https://localhost/path',
        '/next?token=key',
      ]) {
        expect(() => skillRedirect(repo, location), throwsFormatException);
      }
      await expectLater(
        readSkillBytes(
          Stream.fromIterable([
            [1, 2],
            [3, 4],
          ]),
          3,
        ),
        throwsFormatException,
      );
    },
  );
  test(
    'GitHub repository, tree, pasted mirror, custom branch and network folder',
    () {
      const repo = 'https://github.com/example/tools';
      expect(SkillSource.parse(repo).url.toString(), '$repo/archive/HEAD.zip');
      final source = SkillSource.parse(
        'https://fast.example/$repo/tree/dev/skills/agenda',
      );
      expect(source.folder, 'skills/agenda');
      expect(
        source.url.toString(),
        'https://fast.example/$repo/archive/refs/heads/dev.zip',
      );
      final alias = SkillSource.parse(
        repo,
        branch: 'dev',
        prefix: 'https://fast.example',
        folder: 'skills/agenda',
      );
      expect(alias.url, source.url);
      final zipUrl = SkillSource.parse(
        'https://fast.example/$repo/archive/main.zip',
      );
      expect(
        zipUrl.url.toString(),
        'https://fast.example/$repo/archive/main.zip',
      );
      expect(
        SkillSource.parse('https://tools.example/agenda/').url.path,
        '/agenda/SKILL.md',
      );
      expect(
        SkillSource.parse('https://tools.example/pack.zip').url.path,
        '/pack.zip',
      );
    },
  );
  test(
    'private addresses and credential-bearing paths rejected before network use',
    () {
      for (final url in [
        'http://example.net/a.zip',
        'https://localhost/test',
        'https://127.0.0.1/test',
        'https://192.168.1.20/a.zip',
        'https://[::1]/a.zip',
        'https://key@example.net/test',
        'https://example.net/test?token=demo',
        'https://example.net/test#demo',
        'https://github.com/org/repo/tree/main/a/../b',
      ]) {
        expect(
          () => SkillSource.parse(url),
          throwsFormatException,
          reason: url,
        );
      }
      for (final prefix in [
        'https://127.0.0.1',
        'http://example.net',
        'https://key@fast.example',
      ]) {
        expect(
          () =>
              SkillSource.parse('https://github.com/org/repo', prefix: prefix),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'GitHub archive keeps only skill Python source, separate from references',
    () {
      final files = zip({
        'repo-main/skills/agenda/SKILL.md': md,
        'repo-main/skills/agenda/references/text.md': '步骤',
        'repo-main/skills/agenda/scripts/main.py': 'print("hello")',
        'repo-main/skills/agenda/scripts/lib/helper.py': 'value = 1',
        'repo-main/skills/agenda/scripts/.private/test.py': 'skip',
        'repo-main/skills/agenda/other.py': 'skip',
        'repo-main/skills/agenda/scripts/test.sh': '不应导入',
        'repo-main/skills/agenda/scripts/other/SKILL.md': '不可作为技能导入',
        'repo-main/skills/agenda/references/.private/note.md': '不应导入',
        'repo-main/skills/agenda/references/other/SKILL.md': '不可作为技能导入',
        'repo-main/skills/agenda/references/binary.exe': '不应导入',
        'repo-main/skills/agenda-two/SKILL.md': '无效',
      });
      final item = SkillPackage(
        '测试',
        subdirectory: 'skills/agenda',
      ).fromBytes(files, github: true).single;
      expect(item.name, 'agenda');
      expect(item.description, '编写会议议程');
      expect(item.body, '核实时间。');
      expect(item.enabled, isFalse);
      expect(item.references, {'references/text.md': '步骤'});
      expect(item.toJson()['scripts'], {
        'scripts/main.py': 'print("hello")',
        'scripts/lib/helper.py': 'value = 1',
      });
    },
  );

  test(
    'ZIP rejects unsafe paths, exclusions, oversized files and bad metadata',
    () {
      for (final path in ['../a.txt', '/a.txt', r'a\b.txt', 'C:/a.txt']) {
        final bytes = zip({'SKILL.md': md, path: 'data'});
        // ZipEncoder normalizes backslashes. Restore the input in both headers.
        if (path.contains(r'\')) {
          for (var i = 1; i < bytes.length; i++) {
            if (bytes[i] == 47 && bytes[i - 1] == 97) bytes[i] = 92;
          }
        }
        expect(
          () => SkillPackage('测试').fromBytes(bytes),
          throwsFormatException,
          reason: path,
        );
      }
      for (final bytes in [
        zip({'SKILL.md': md, 'references/huge.md': 'a' * (maxSkillFile + 1)}),
        zip({'SKILL.md': md.replaceFirst('name:', 'unknown:')}),
        zip({'SKILL.md': md.replaceFirst('description:', 'unknown:')}),
        zip({'SKILL.md': '无描述'}),
      ]) {
        expect(
          () => SkillPackage('测试').fromBytes(bytes),
          throwsFormatException,
        );
      }
    },
  );

  test('local folder imports support CRLF and multiple previews', () async {
    final dir = await Directory.systemTemp.createTemp('luma-skills');
    addTearDown(() => dir.delete(recursive: true));
    for (final name in ['a', 'b']) {
      await Directory('${dir.path}/$name/references').create(recursive: true);
      await File(
        '${dir.path}/$name/SKILL.md',
      ).writeAsString(md.replaceAll('\n', '\r\n').replaceFirst('agenda', name));
      await File('${dir.path}/$name/references/a.txt').writeAsString(name);
    }
    final items = await SkillPackage('本机目录').fromDirectory(dir);
    expect(items.map((s) => s.name), unorderedEquals(['a', 'b']));
    for (final item in items) {
      expect(item.references.values.single, item.name);
    }
  });
}
