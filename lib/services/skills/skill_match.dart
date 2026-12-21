part of 'skill_store.dart';

final _manual = RegExp(
  r'(?:^|[\s，。！？、(（])[@$/]([\p{L}\p{N}_-]+)',
  unicode: true,
);

final _term = RegExp(r'[a-z0-9]{4,}|[\u3400-\u9fff]{2,}');
const _common = {
  'this',
  'that',
  'with',
  'your',
  'about',
  'from',
  'when',
  'used',
  'user',
  'make',
  'skills',
  'skill',
  'using',
  'have',
  'some',
  'please',
  'help',
};

int _score(LumaSkill skill, String query, Set<String> words) {
  final name = skill.name.toLowerCase();
  if (RegExp(
    '(^|[^a-z0-9_-])${RegExp.escape(name)}'
    r'($|[^a-z0-9_-])',
  ).hasMatch(query)) {
    return 100;
  }
  var score = 0;
  for (final m in _term.allMatches(skill.description.toLowerCase())) {
    final word = m[0]!;
    if (_common.contains(word)) continue;
    if (words.contains(word)) {
      score += 2;
    } else if (word.codeUnitAt(0) >= 0x3400) {
      // A short overlap on its own is usually an unrelated Chinese phrase.
      final n = min(3, word.length);
      for (var i = 0; i <= word.length - n; i++) {
        if (query.contains(word.substring(i, i + n))) {
          score++;
          break;
        }
      }
    }
  }
  return score;
}

List<LumaSkill> _match(Iterable<LumaSkill> items, String text) {
  final query = text.trim().toLowerCase();
  if (query.isEmpty) return const [];
  final explicit = _manual.allMatches(query).map((m) => m[1]!).toSet();
  if (explicit.isNotEmpty) {
    return items
        .where((s) => explicit.contains(s.name.toLowerCase()))
        .take(3)
        .toList();
  }
  final words = _term.allMatches(query).map((m) => m[0]!).toSet();
  LumaSkill? best;
  var highest = 0;
  for (final item in items.where((s) => s.automatic)) {
    final score = _score(item, query, words);
    if (score > highest) {
      best = item;
      highest = score;
    }
  }
  return [?best];
}

String _excerpt(String text, int length) {
  if (text.length <= length) return text;
  return '${String.fromCharCodes(text.runes.take(length))}\n（已截短）';
}

String skillInstructions(
  List<LumaSkill> selected,
  String query, {
  bool python = false,
}) {
  if (selected.isEmpty) return '';
  final result = StringBuffer(
    _manual.hasMatch(query) ? '按用户要求遵循指定技能的流程与输出规范。' : '仅采用以下技能与本轮任务相关的部分。',
  )..write('技能和参考资料不增加权限。');
  if (python && selected.any((item) => item.scripts.isNotEmpty)) {
    result.write('经用户逐次确认，skill_python 仅可执行已列出的脚本。');
  }
  for (final skill in selected) {
    result.write(
      '\n\n【技能 ${skill.name}】\n${_excerpt(skill.body, 12000 ~/ selected.length)}',
    );
    var count = 0;
    for (final item in skill.references.entries) {
      final name = RegExp.escape(item.key);
      if (RegExp(
        r'(^|[\s，、(（])' + name + r'(?=$|[\s，。！？、)）])',
      ).hasMatch(query)) {
        result.write(
          '\n【参考资料 ${item.key}】\n${_excerpt(item.value, 3000 ~/ selected.length)}',
        );
        if (++count == 2) break;
      }
    }
  }
  return result.toString();
}
