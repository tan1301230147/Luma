import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/reply.dart';

void main() {
  test('plain copy preserves paragraph, list, table and code boundaries', () {
    const source = '''## 标题

**正文** 和 `代码`。

1. 苹果
2. 橘子

|项目|数量|
|---|---|
|苹果|3|

```
value = 1
```''';
    final root = Node.tree(parseMessage((source, false)));
    expect(
      root.plainText,
      '标题\n\n正文 和 代码。\n\n1. 苹果\n2. 橘子\n\n项目\t数量\n苹果\t3\n\nvalue = 1\n',
    );
  });
  test(
    'LaTeX in Markdown survives parsing while code keeps its delimiters',
    () {
      const source = r'''分式 $\frac{1}{2}$，以及 \(x_i + y_i\)。

$$
\sum_{i=1}^{n} i
$$

`$x$`

```dart
print('$x$');
```''';
      final root = Node.tree(parseMessage((source, true)));
      Iterable<Node> walk(Node node) sync* {
        yield node;
        for (final child in node.children) {
          yield* walk(child);
        }
      }

      final all = walk(root);
      expect(all.where((n) => n.kind == 'math').map((n) => n.value), [
        r'\frac{1}{2}',
        r'x_i + y_i',
      ]);
      expect(
        all.singleWhere((n) => n.kind == 'displayMath').value,
        r'\sum_{i=1}^{n} i',
      );
      expect(all.singleWhere((n) => n.kind == 'code').value, r'$x$');
      expect(
        all.singleWhere((n) => n.kind == 'block').value[2],
        r"print('$x$');"
        '\n',
      );
    },
  );
}
