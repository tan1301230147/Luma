import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/domain/conversation/conversation.dart';

void main() {
  test('分批读取保留独立快照，停止重试仍可查看全部已收分片', () {
    final turn = Turn('问', '甲')
      ..answer = '原回答'
      ..regenerate('乙', endpoint: 'b');
    final version = turn.current;
    const chunk = '中文🙂\n';
    for (var i = 0; i < 1024; i++) {
      version.appendText(chunk);
    }
    final snapshot = turn.toJson();
    version
      ..appendText('结')
      ..appendText('尾');
    turn.finish(stopped: true);

    expect(turn.answer, '原回答');
    expect(version.status, AnswerStatus.stopped);
    expect(version.answer, '${chunk * 1024}结尾');
    final restored = Turn.from(snapshot);
    expect(restored.current.answer, chunk * 1024);
    expect(restored.status, AnswerStatus.streaming);
  });

  test('续写快照包含待确认前缀，完整重放后只追加新分片', () {
    const prefix = '旧回答🙂第一个段落。第二个段落。';
    final turn = Turn('问', '甲')
      ..answer = prefix
      ..finish(stopped: true)
      ..beginContinuation();
    final version = turn.current;
    version.appendText('旧回答🙂');
    final snapshot = turn.toJson();
    expect(turn.answer, prefix);
    version
      ..appendText('第一个段落。')
      ..appendText('第二个段落。新')
      ..appendText('内容');
    turn.finish();
    expect(turn.answer, '$prefix新内容');
    expect(turn.status, AnswerStatus.success);
    turn.undoContinuation();
    expect(turn.answer, prefix);
    expect(turn.status, AnswerStatus.stopped);

    final restored = Thread('a')..turns.add(Turn.from(snapshot));
    restored.recoverInterrupted();
    expect(restored.turns.single.status, AnswerStatus.interrupted);
    expect(restored.turns.single.answer, '$prefix旧回答🙂');
  });

  test('同步读取、覆盖和再次追加都使用最新文本和上下文预算', () {
    final turn = Turn('q', '甲');
    final thread = Thread('a')
      ..turns.add(turn)
      ..turns.add(Turn('now', '甲'));
    final version = turn.current;
    version.appendText('abc');
    expect(turn.status, AnswerStatus.success);
    expect(thread.context(maxTokens: 15), hasLength(3));
    version
      ..appendText('中' * 500)
      ..appendText('末尾');
    expect(thread.context(maxTokens: 15), hasLength(1));
    version
      ..appendText('应被覆盖')
      ..answer = ''
      ..appendText('');
    expect(turn.status, AnswerStatus.streaming);
    version
      ..appendText('x')
      ..appendText('yz');
    expect(thread.context(maxTokens: 15)[1]['content'], 'xyz');
  });
}
