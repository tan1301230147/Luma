import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/shared/markdown/document.dart';

void main() {
  test('流式补全只影响显示，结束去除临时格式', () async {
    final parser = MarkdownStreamParser();
    const source = '普通 **重点';
    final interim = (await parser.parse(source, rich: false))!;
    expect(interim.descendants('strong').single.plainText, '重点');
    final finalDoc = (await parser.parse(source, rich: true))!;
    expect(finalDoc.plainText, source);
    for (final entry in {
      '见 [说明](https://exa': '见 说明',
      '示例 `abc': '示例 abc',
      r'公式 $\frac{1': '公式',
      '内容 ![说明](http': '内容',
      '表格\n\n|甲|乙|': '表格',
      '价格 \$20': '价格 \$20',
      '~~~\n**原样': '**原样',
    }.entries) {
      final node = await parser.parse(entry.key, rich: false);
      expect(node?.plainText.trim(), entry.value, reason: entry.key);
    }
  });

  test('只给已闭合围栏提前高亮，保持旧快照', () async {
    final parser = MarkdownStreamParser();
    const code = '```rust\nfn main() {}\n';
    final open = await parser.parse(code, rich: false);
    final closed = await parser.parse('$code```\n\n续', rich: false);
    expect(open!.children.single.value[3], isEmpty);
    expect(closed!.children.first.value[3], isNotEmpty);
  });

  test('追加、回退和中间编辑保持链接、公式和最终结果', () async {
    final parser = MarkdownStreamParser();
    for (final source in [
      '[说明][a]\n\n甲\n\n乙\n\n丙\n\n尾',
      '[说明][a]\n\n甲\n\n乙\n\n丙\n\n尾\n\n[a]: https://example.org',
      r'中文 $x$'
          '\n\n甲\n\n乙\n\n丙',
      r'中文 $y$'
          '\n\n甲\n\n乙\n\n丙丁',
      '短',
    ]) {
      final result = (await parser.parse(source, rich: false))!;
      final expected = Node.tree(parseMessage((source, false)));
      expect(result.plainText, expected.plainText);
      expect(
        result.descendants('link').map((n) => n.value),
        expected.descendants('link').map((n) => n.value),
      );
    }
  });

  test('append reuses settled paragraphs, tables and fences', () async {
    final parser = MarkdownStreamParser();
    const source = '中文🙂\n\n| 列 |\n|---|\n| 值 |\n\n```dart\n42\n```\n\n尾';
    final before = (await parser.parse(source, rich: false))!;
    final after = (await parser.parse('$source段', rich: false))!;
    expect(before.children.map((n) => n.kind), ['p', 'table', 'block', 'p']);
    expect(after.children.last.plainText, '尾段');
    expect(before.children.last.plainText, '尾');
    for (var i = 0; i < 3; i++) {
      expect(after.children[i], same(before.children[i]));
    }
  });
}
